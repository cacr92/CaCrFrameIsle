import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var isOpening = false
    @State private var files: [URL] = []
    @State private var openError: String?

    var body: some View {
        Group {
            if files.isEmpty {
                welcome
            } else {
                MediaBrowser(files: files)
                    .id(files)
                    .toolbar {
                        Button("打开…", systemImage: "folder") { isOpening = true }
                            .help("打开图片或视频 (⌘O)")
                    }
            }
        }
        .frame(minWidth: 560, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
        .focusedSceneValue(\.openMedia, $isOpening)
        .fileImporter(isPresented: $isOpening, allowedContentTypes: [.image, .movie],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                if !urls.isEmpty { files = urls }
            case .failure(let error):
                openError = error.localizedDescription
            }
        }
        .onOpenURL { url in
            if url.isFileURL { files = [url] }
        }
        .alert("无法打开文件", isPresented: Binding(
            get: { openError != nil },
            set: { if !$0 { openError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(openError ?? "")
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
                .accessibilityHidden(true)
            Text("CaCrFrameIsle")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
            Text("选择 Mac 上的图片或视频，支持一次打开多个文件。")
                .foregroundStyle(.secondary)
            Button("打开文件…", systemImage: "folder") { isOpening = true }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .padding(.top, 12)
        }
        .padding()
    }
}

private struct MediaBrowser: View {
    let files: [URL]
    @State private var index = 0

    var body: some View {
        MediaPreview(url: files[index])
            .id(files[index])
            .navigationTitle(files[index].lastPathComponent)
            .toolbar {
                if files.count > 1 {
                    ToolbarItemGroup {
                        Button("上一个", systemImage: "chevron.left") { index -= 1 }
                            .disabled(index == 0)
                            .keyboardShortcut(.leftArrow, modifiers: .command)
                        Text("\(index + 1) / \(files.count)")
                            .monospacedDigit()
                        Button("下一个", systemImage: "chevron.right") { index += 1 }
                            .disabled(index == files.count - 1)
                            .keyboardShortcut(.rightArrow, modifiers: .command)
                    }
                }
            }
    }
}
