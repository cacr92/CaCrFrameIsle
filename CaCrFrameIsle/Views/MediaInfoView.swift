import SwiftUI

struct RevealFileButton: View {
    let item: MediaItem

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        } label: {
            Label {
                Text("在访达中显示")
            } icon: {
                Image(systemName: "folder").foregroundStyle(Color.accentColor)
            }
        }
        .help(item.url.path)
        .accessibilityIdentifier("revealFile")
    }
}

/// 短值靠右对齐。窄面板或较长的镜头、描述文件名称换行后与字段名对齐。
private struct PropertyStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.foregroundStyle(.secondary)
        let value = configuration.content.foregroundStyle(.primary).textSelection(.enabled)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                label.fixedSize()
                Spacer(minLength: 8)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                label
                value.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MediaInfoView: View {
    let item: MediaItem
    let details: MediaFile.Details?
    var origin: String?
    var trackInfo: VideoTrackInfo?
    var preview: CGImage?
    var rawSource: MediaFile?
    var review: ReviewMarksStore?
    @State var histogram = PreviewHistogram()
    var openCompanion: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            header
            properties
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let companion = item.companion, let openCompanion {
                    Button(
                        "查看对应 \(companion.format.rawValue)", systemImage: "rectangle.on.rectangle",
                        action: openCompanion
                    )
                    .help(companion.url.lastPathComponent)
                    .accessibilityIdentifier("openCompanion")
                }
                RevealFileButton(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind == .photo ? "photo" : "film")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(item.name)
                if let folder = item.directory {
                    Label {
                        Text(origin ?? folder.lastPathComponent)
                    } icon: {
                        Image(systemName: "folder").foregroundStyle(Color.accentColor)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.path)
                } else {
                    Text(item.kind.rawValue).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    @ViewBuilder private func tracks(_ info: VideoTrackInfo) -> some View {
        if !info.codecs.isEmpty || info.nominalRate != nil || info.estimatedDataRate != nil {
            Section("视频轨道") {
                if !info.codecs.isEmpty {
                    LabeledContent("视频编码", value: info.codecs.joined(separator: "、"))
                }
                if let rate = info.nominalRate {
                    let value = rate.formatted(.number.precision(.fractionLength(0...3)))
                    LabeledContent("标称帧率", value: "\(value) fps")
                        .help("视频轨标称值，逐场存储的视频可能报告场率。")
                }
                if let rate = info.estimatedDataRate {
                    let value = (rate / 1000).formatted(.number.precision(.fractionLength(0...2)))
                    LabeledContent("估算码率", value: rate < 1000 ? "\(rate.formatted()) bit/s" : "\(value) kb/s")
                        .help("仅指首条视频轨，不含音频。")
                }
            }
        }
        if let audio = info.audio {
            Section(audio.count > 1 ? "音频轨道 · 首轨信息" : "音频轨道") {
                LabeledContent("音轨数量", value: String(audio.count))
                if let codec = audio.codec { LabeledContent("音频编码", value: codec) }
                if let count = audio.channels { LabeledContent("声道数", value: String(count)) }
                if let rate = audio.sampleRate { LabeledContent("采样率", value: "\(rate.formatted()) Hz") }
            }
        }
    }

    @ViewBuilder private func reviewControls(_ review: ReviewMarksStore) -> some View {
        let mark = review.mark(for: item.url)
        Group {
            reviewRatingRow(review, mark)
            reviewLabelRow(review, mark)
            reviewPickRow(review, mark)
        }
        .disabled(review.isLoading)
        ReviewSaveStatus(review: review, url: item.url)
    }

    private func reviewRatingRow(_ review: ReviewMarksStore, _ mark: ReviewMark) -> some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    review.set(
                        ReviewMark(
                            rating: mark.rating == star ? 0 : star, label: mark.label, pick: mark.pick),
                        for: item.url)
                } label: {
                    Image(systemName: star <= mark.rating ? "star.fill" : "star")
                        .foregroundStyle(.yellow)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(star) 星")
            }
            Spacer(minLength: 0)
            Button("撤销", systemImage: "arrow.uturn.backward") {
                review.undo()
            }
            .disabled(!review.canUndo)
            .accessibilityIdentifier("reviewUndo")
        }
        .accessibilityIdentifier("reviewRating")
    }

    private func reviewLabelRow(_ review: ReviewMarksStore, _ mark: ReviewMark) -> some View {
        HStack {
            Menu {
                ForEach(ReviewLabel.allCases, id: \.self) { label in
                    Button(label.title) {
                        review.set(
                            ReviewMark(rating: mark.rating, label: label, pick: mark.pick), for: item.url)
                    }
                }
            } label: {
                Label("色标：\(mark.label.title)", systemImage: "circle.fill")
                    .foregroundStyle(labelColor(mark.label))
            }
            Spacer(minLength: 0)
        }
    }

    private func reviewPickRow(_ review: ReviewMarksStore, _ mark: ReviewMark) -> some View {
        HStack {
            Button(mark.pick == .keep ? "已保留" : "保留", systemImage: "checkmark.circle") {
                review.set(
                    ReviewMark(
                        rating: mark.rating, label: mark.label, pick: mark.pick == .keep ? .none : .keep),
                    for: item.url)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("reviewKeep")
            Button(mark.pick == .reject ? "已淘汰" : "淘汰", systemImage: "xmark.circle") {
                review.set(
                    ReviewMark(
                        rating: mark.rating, label: mark.label,
                        pick: mark.pick == .reject ? .none : .reject),
                    for: item.url)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("reviewReject")
            Spacer(minLength: 0)
        }
    }

    private func labelColor(_ label: ReviewLabel) -> Color {
        switch label {
        case .none: .secondary
        case .red: .red
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        }
    }

    private var properties: some View {
        Form {
            Section("文件信息") {
                if let type = details?.imageType {
                    LabeledContent("图片格式", value: type.preferredFilenameExtension?.uppercased() ?? type.identifier)
                } else if !item.url.pathExtension.isEmpty {
                    LabeledContent("扩展名", value: item.url.pathExtension.uppercased())
                } else {
                    LabeledContent("类型", value: item.kind.rawValue)
                }
                if let details {
                    if let dimensions = details.dimensions { LabeledContent("尺寸", value: dimensions) }
                    if let duration = details.time { LabeledContent("时长", value: duration) }
                    LabeledContent("文件大小", value: details.size)
                    if let modified = details.modified {
                        LabeledContent("修改时间", value: modified.formatted(date: .numeric, time: .shortened))
                    }
                }
            }
            if let details, item.kind == .photo, details.hasColorInfo {
                Section("色彩") {
                    if let model = details.colorModel { LabeledContent("颜色模型", value: model) }
                    if let depth = details.bitDepth { LabeledContent("每通道位深", value: "\(depth) 位") }
                    if let alpha = details.hasAlpha { LabeledContent("Alpha 通道", value: alpha ? "有" : "无") }
                    if let profile = details.profile { LabeledContent("描述文件", value: profile) }
                }
            }
            if let preview, item.kind == .photo {
                HistogramSection(image: preview, rawSource: rawSource, model: histogram)
            }
            if let review, item.kind == .photo, item.cloud == .local {
                Section("评分与标记") { reviewControls(review) }
            }
            if let trackInfo, item.kind == .movie { tracks(trackInfo) }
            if let details, item.kind == .photo, details.hasRightsInfo {
                Section("说明与位置") {
                    if let caption = details.caption { Text(caption).textSelection(.enabled) }
                    if !details.keywords.isEmpty {
                        LabeledContent("关键词", value: details.keywords.joined(separator: "、"))
                    }
                    if let location = details.location { LabeledContent("GPS 坐标", value: location) }
                }
            }
            if let details, item.kind == .photo, details.hasCaptureInfo {
                Section("拍摄信息") {
                    if let captured = details.captureTimeText { LabeledContent("拍摄时间", value: captured) }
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
                        LabeledContent("曝光时间", value: value)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(PropertyStyle())
        .monospacedDigit()
    }
}

extension MediaFile.Details {
    // EXIF 时间未必带有时区。只调整日期分隔符，保留原始钟点和偏移量。
    var captureTimeText: String? {
        captured?.replacingOccurrences(
            of: #"^([0-9]{4}):([0-9]{2}):([0-9]{2})(?=\s|$)"#, with: "$1-$2-$3", options: .regularExpression)
    }

    fileprivate var hasColorInfo: Bool {
        bitDepth != nil || colorModel != nil || profile != nil || hasAlpha != nil
    }
}

private struct ReviewSaveStatus: View {
    let review: ReviewMarksStore
    let url: URL

    var body: some View {
        if let reason = review.failures[url] ?? review.failures.values.first {
            VStack(alignment: .leading, spacing: 5) {
                Label("有 \(review.failures.count) 项选片标记尚未保存", systemImage: "exclamationmark.triangle")
                    .font(.callout.weight(.medium))
                Text(reason).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("重新保存", action: review.retry)
                    .accessibilityIdentifier("reviewRetry")
            }
        } else {
            let message = review.isSaving ? "正在保存选片标记…" : "标记保存在应用容器的 XMP 边车中，不改动原图。"
            Text(review.isLoading ? "正在读取选片标记…" : message)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
