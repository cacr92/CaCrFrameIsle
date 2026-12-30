import SwiftUI
import UniformTypeIdentifiers

struct MovieCaptionLayer: View {
    let movie: MoviePlayback
    @Bindable var tracks: MovieTracks
    @State private var file: URL?
    @State private var failed = false

    var body: some View {
        let request = file
        GeometryReader { area in
            if let text = tracks.external?.text(at: movie.position - tracks.subtitleDelay) {
                Text(verbatim: text)
                    .font(.system(size: min(34, max(14, area.size.width / 38)), weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .lineLimit(4)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 10)
                    .padding(.bottom, max(10, area.size.height * 0.055))
            }
        }
        .allowsHitTesting(false)
        .fileImporter(
            isPresented: $tracks.pickingSubtitles,
            allowedContentTypes: ["srt", "vtt", "ass", "ssa"].compactMap { UTType(filenameExtension: $0) }
        ) { result in
            switch result {
            case .success(let url): file = url
            case .failure(let error): failed = (error as? CocoaError)?.code != .userCancelled
            }
        }
        .task(id: request) {
            guard let request else { return }
            defer { if file == request { file = nil } }
            do {
                try await movie.importSubtitle(request)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .alert("无法载入字幕", isPresented: $failed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请选择已下载到本机的 UTF-8 编码 SRT、WebVTT、ASS 或 SSA 字幕文件，大小不能超过 4 MB。")
        }
    }
}
