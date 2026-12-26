import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var browser: BrowserModel

    var body: some View {
        // 任务可能延后启动，必须使用与任务标识对应的请求。
        let request = browser.request
        Group {
            if browser.library == nil {
                welcome
            } else {
                MediaBrowser(browser: browser).id(browser.library?.id)
            }
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity)
        .focusedSceneValue(\.browser, browser)
        .fileImporter(
            isPresented: $browser.isPicking,
            allowedContentTypes: browser.picker == .files ? [.image, .movie] : [.folder],
            allowsMultipleSelection: browser.picker == .files
        ) { result in
            switch result {
            case .success(let urls): browser.open(urls)
            case .failure(let error): browser.openError = error.localizedDescription
            }
        }
        .task(id: request?.id) {
            if let request { await browser.load(request) }
        }
        .overlay {
            if browser.isLoading {
                ProgressView("正在读取…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .alert(
            "无法打开",
            isPresented: Binding(
                get: { browser.openError != nil },
                set: { if !$0 { browser.openError = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(browser.openError ?? "")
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
            Text("打开图片、视频或整个文件夹。原文件会保持不变。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("打开文件夹…", systemImage: "folder") { browser.choose(.folder) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("openFolder")
                Button("打开文件…", systemImage: "photo.on.rectangle") { browser.choose(.files) }
                    .accessibilityIdentifier("openFiles")
            }
            .controlSize(.large)
            .padding(.top, 12)
        }
        .padding()
    }
}

private struct MediaBrowser: View {
    @State private var decoder = PhotoDecoder()
    @Bindable var browser: BrowserModel

    var body: some View {
        NavigationSplitView {
            MediaSidebar(browser: browser)
                .navigationSplitViewColumnWidth(min: 205, ideal: 248, max: 400)
        } detail: {
            Group {
                if let item = browser.selected {
                    MediaPreview(item: item, decoder: decoder, showInfo: $browser.showInfo)
                        .id(item.previewID)
                } else {
                    ContentUnavailableView(
                        "没有匹配的文件", systemImage: "magnifyingglass",
                        description: Text("修改文件名或类型筛选条件。"))
                }
            }
            .task(id: browser.automaticRefresh) { await browser.watchFolder() }
            .navigationTitle(browser.selected?.name ?? "CaCrFrameIsle")
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Menu("打开", systemImage: "folder") {
                        Button("打开文件…") { browser.choose(.files) }
                        Button("打开文件夹…") { browser.choose(.folder) }
                        if browser.library?.folder != nil {
                            Divider()
                            Toggle("自动刷新当前文件夹", isOn: $browser.automaticRefresh)
                        }
                    }
                    if browser.library?.folder != nil {
                        Button("刷新文件夹", systemImage: "arrow.clockwise") { browser.refresh() }
                            .disabled(browser.request != nil)
                            .help("刷新文件夹")
                            .accessibilityIdentifier("refreshFolder")
                    }
                    Button("上一个", systemImage: "chevron.left") { browser.move(by: -1) }
                        .disabled(!browser.canMove(by: -1))
                        .keyboardShortcut(.leftArrow, modifiers: .command)
                        .accessibilityIdentifier("previous")
                    Button("下一个", systemImage: "chevron.right") { browser.move(by: 1) }
                        .disabled(!browser.canMove(by: 1))
                        .keyboardShortcut(.rightArrow, modifiers: .command)
                        .accessibilityIdentifier("next")
                }
                ToolbarItem {
                    Toggle("文件信息", systemImage: "info.circle", isOn: $browser.showInfo)
                        .disabled(browser.selected == nil)
                        .keyboardShortcut("i")
                        .accessibilityIdentifier("showInfo")
                }
            }
        }
    }
}
