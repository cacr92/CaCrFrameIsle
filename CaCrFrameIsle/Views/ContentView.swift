import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var browser: BrowserModel

    var body: some View {
        // 任务可能延后启动，必须使用与任务标识对应的请求。
        let request = browser.request
        @Bindable var movies = browser.movies
        Group {
            if browser.library == nil && browser.folders.entries.isEmpty {
                WelcomeView(browser: browser)
            } else {
                MediaBrowser(browser: browser)
            }
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity)
        .focusedSceneValue(\.browser, browser)
        .sheet(isPresented: $movies.showingList) {
            MovieList(browser: browser, showsCloseButton: true) { movies.showingList = false }
        }
        .fileImporter(
            isPresented: $browser.isPicking,
            allowedContentTypes: browser.picker == .files ? [.image] + MovieEngine.fileTypes : [.folder],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): browser.open(urls, directories: browser.picker == .folder)
            case .failure(let error): browser.pickerFailed(error)
            }
        }
        .fileDialogConfirmationLabel(browser.picker == .folder ? "添加" : "打开")
        .fileDialogMessage(
            browser.picker == .folder
                ? "可多选。自动扫描所选文件夹及其子文件夹中的图片和视频。"
                : "选择要查看的图片或视频，可多选。"
        )
        .task(id: request?.id) {
            if let request { await browser.load(request) }
        }
        .overlay {
            if browser.isLoading && browser.library != nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(request?.photo != nil ? "正在重新读取图片…" : (request?.refreshing == nil ? "正在打开…" : "正在刷新文件夹…"))
                        .font(.body.weight(.medium))
                }
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
            }
        }
        .alert(
            browser.openError ?? "",
            isPresented: Binding(
                get: { browser.openError != nil },
                set: { if !$0 { browser.openError = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(browser.openErrorMessage ?? "")
        }
    }
}

private struct MediaBrowser: View {
    @State private var decoder = PhotoDecoder.shared
    private var thumbnails: ThumbnailCache { browser.thumbnails }
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var controls = ViewingControls()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Bindable var browser: BrowserModel

    private var visibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { browser.immersive ? .detailOnly : columns },
            set: { if !browser.immersive { columns = $0 } })
    }

    private var hiddenTitle: ToolbarDefaultItemKind? {
        if #available(macOS 15, *), browser.immersive { return .title }
        return nil
    }

    var body: some View {
        NavigationSplitView(columnVisibility: visibility) {
            FolderSidebar(browser: browser)
                .navigationSplitViewColumnWidth(min: 180, ideal: 224, max: 360)
        } detail: {
            VStack(spacing: 0) {
                preview
                if browser.library != nil {
                    MediaStrip(browser: browser, thumbnails: thumbnails)
                }
            }
            .background(.background, ignoresSafeAreaEdges: [])
            .task(id: browser.automaticRefresh) { await browser.watchFolder() }
            .navigationTitle(
                browser.selected?.name ?? browser.branch?.name ?? browser.library?.folder?.lastPathComponent
                    ?? (browser.library?.combined == true ? "全部文件夹" : "图片与视频")
            )
            .toolbar { toolbar }
        }
        .onChange(of: browser.folders.entries.isEmpty, initial: true) {
            columns = browser.folders.entries.isEmpty ? .detailOnly : .all
        }
        .toolbar(removing: hiddenTitle)
        .toolbar(browser.immersive ? .hidden : .automatic, for: .windowToolbar)
        .ignoresSafeArea(.container, edges: browser.immersive ? .all : [])
        .background { ViewingWindow(browser: browser, controls: controls) }
        .onChange(of: browser.immersive, initial: true) {
            controls.hovering = false
            controls.reveal()
        }
        .onChange(of: voiceOver) {
            if voiceOver { controls.reveal() }
        }
        .onChange(of: browser.selected?.id) {
            if browser.immersive && browser.selected == nil { browser.immersive = false }
        }
        .task(id: browser.immersive && controls.visible && !voiceOver) {
            if browser.immersive && controls.visible && !voiceOver { await controls.hideWhenIdle() }
        }
    }

    private var preview: some View {
        ZStack(alignment: .top) {
            if let item = browser.selected {
                ComparisonLayout(browser: browser, item: item) {
                    MediaPreview(
                        item: item, decoder: decoder, showInfo: $browser.inspectorVisible, thumbnails: thumbnails,
                        browser: browser, origin: browser.library?.sourceName(for: item), paging: browser.paging,
                        immersive: browser.immersive, fullScreen: browser.isFullScreen,
                        viewingControls: controls, manualRefreshID: browser.manualRefreshID,
                        onSettled: browser.isArrival(item)
                            ? { browser.finishArrival(item, stamp: $0) } : nil,
                        openCompanion: browser.inspectorVisible && browser.canOpenCompanion(of: item)
                            ? { browser.selectCompanion(of: item) } : nil
                    )
                    .id(item.previewID)
                }
            } else if browser.library == nil {
                WelcomeView(browser: browser)
            } else {
                emptyResults
            }
            if browser.immersive {
                if !browser.isFullScreen { WindowDragArea().frame(height: 54) }
                ViewingHeader(browser: browser, controls: controls)
                    .environment(\.colorScheme, .dark)
                    .opacity(controls.visible ? 1 : 0)
                    .allowsHitTesting(controls.visible)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controls.visible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: browser.immersive ? .all : [])
        .background { if browser.immersive { Color.black.ignoresSafeArea() } }
        .onContinuousHover { phase in
            if browser.immersive, case .active = phase { controls.reveal() }
        }
    }

    private var emptyResults: some View {
        let query = browser.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = browser.kind?.rawValue ?? "文件"
        let count = browser.scopeCount
        return PreviewMessage(
            symbol: "magnifyingglass",
            title: query.isEmpty ? "这里没有\(type)" : "没有匹配的\(type)",
            message: query.isEmpty
                ? "切换到“全部”即可查看当前范围内的 \(count) 项文件。"
                : "试试其他关键词，或清除筛选以查看全部 \(count) 项。"
        ) {
            Button("清除筛选", systemImage: "arrow.counterclockwise") { browser.clearFilters() }
                .buttonStyle(.borderedProminent)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Menu("打开", systemImage: "folder") {
                Button("添加文件夹…", systemImage: "folder.badge.plus") { browser.choose(.folder) }
                Button("打开文件…", systemImage: "photo.on.rectangle") { browser.choose(.files) }
                if !browser.folders.entries.isEmpty {
                    Divider()
                    if browser.folders.entries.count > 1 {
                        Button("全部文件夹", systemImage: "square.grid.2x2") { browser.browse() }
                    }
                    ForEach(browser.folders.entries) { entry in
                        Button(browser.folders.displayName(for: entry), systemImage: "folder") {
                            browser.browse(entry)
                        }
                        .help(entry.path)
                    }
                }
                if browser.library?.folder != nil {
                    Divider()
                    Toggle("自动刷新当前文件夹", isOn: $browser.automaticRefresh)
                }
            }
            .help("打开文件或添加文件夹")
            if browser.library?.folder != nil || browser.library?.combined == true {
                Button("刷新文件夹", systemImage: "arrow.clockwise") { browser.refresh() }
                    .disabled(browser.request != nil)
                    .help("刷新文件夹")
                    .accessibilityIdentifier("refreshFolder")
            } else if browser.canReloadPhoto {
                Button("重新读取当前图片", systemImage: "arrow.clockwise") { browser.reloadPhoto() }
                    .disabled(browser.request != nil)
                    .help("重新读取当前图片")
                    .accessibilityIdentifier("reloadPhoto")
            }
        }
        ToolbarItemGroup {
            Button("上一个", systemImage: "chevron.left") { browser.move(by: -1) }
                .disabled(!browser.canMove(by: -1))
                .help("上一个 (← 或 ↑)")
                .accessibilityIdentifier("previous")
            Button("下一个", systemImage: "chevron.right") { browser.move(by: 1) }
                .disabled(!browser.canMove(by: 1))
                .help("下一个 (→ 或 ↓)")
                .accessibilityIdentifier("next")
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.fixed)
        }
        ToolbarItemGroup {
            Button("无边框查看", systemImage: "arrow.up.left.and.arrow.down.right") {
                browser.immersive = true
            }
            .disabled(browser.selected == nil)
            .help("无边框查看 (⇧⌘F)")
            .accessibilityIdentifier("immersive")
            Toggle("文件信息", systemImage: "info.circle", isOn: $browser.inspectorVisible)
                .disabled(browser.selected == nil)
                .help("显示或隐藏文件信息 (⌘I)")
                .accessibilityIdentifier("showInfo")
        }
    }
}
