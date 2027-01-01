import AppKit
import SwiftUI

#if !FRAMEISLE_TEST_HOST
    @main
#endif
struct CaCrFrameIsleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var folders = FolderCatalog(defaults: .standard)
    @State private var history = MovieHistory(defaults: .standard)
    @FocusedValue(\.browser) private var browser
    private let updates = SoftwareUpdates()

    var body: some Scene {
        WindowGroup("CaCrFrameIsle") {
            ViewerWindow(folders: folders, history: history)
        }
        .defaultSize(width: 1060, height: 700)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updates: updates)
            }
            CommandGroup(after: .newItem) {
                Button("打开文件…") { browser?.choose(.files) }
                    .keyboardShortcut("o")
                    .disabled(browser == nil)
                Button("添加文件夹…") { browser?.choose(.folder) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(browser == nil)
            }
            CommandMenu("播放") {
                Button("视频播放列表…") { browser?.movies.showingList = true }
                    .disabled(browser?.movieIndices.isEmpty != false)
                Divider()
                if let movie = browser?.currentMovie, movie.instance != nil {
                    Button("播放或暂停（空格）", action: movie.togglePlayback)
                    Divider()
                    MovieOptions(movie: movie, speed: movie.speed)
                } else {
                    MovieHistoryOptions(history: history)
                }
            }
            SidebarCommands()
            CommandGroup(after: .sidebar) {
                Button("搜索文件名") { browser?.findFilename() }
                    .keyboardShortcut("f")
                    .disabled(browser?.library == nil)
                Button(browser?.immersive == true ? "退出无边框查看" : "无边框查看") {
                    browser?.immersive.toggle()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(browser?.selected == nil && browser?.immersive != true)
                Button(browser?.inspectorVisible == true ? "隐藏文件信息" : "显示文件信息") {
                    browser?.inspectorVisible.toggle()
                }
                .keyboardShortcut("i")
                .disabled(browser?.selected == nil)
                Divider()
                Group {
                    Button("上一个") { browser?.move(by: -1) }
                        .keyboardShortcut(.leftArrow, modifiers: .command)
                        .disabled(browser?.canMove(by: -1) != true)
                    Button("下一个") { browser?.move(by: 1) }
                        .keyboardShortcut(.rightArrow, modifiers: .command)
                        .disabled(browser?.canMove(by: 1) != true)
                    Button("第一项") { browser?.moveToEdge(last: false) }
                        .keyboardShortcut(.upArrow, modifiers: .command)
                        .disabled(browser?.canMove(by: -1) != true)
                    Button("最后一项") { browser?.moveToEdge(last: true) }
                        .keyboardShortcut(.downArrow, modifiers: .command)
                        .disabled(browser?.canMove(by: 1) != true)
                }
                .disabled(browser?.viewing.editingSearch == true)
            }
        }

        Settings {
            UpdateSettings(updates: updates)
        }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let store = ReviewMarksStore.shared
        guard store.hasUnsavedChanges else { return .terminateNow }
        Task {
            let mayQuit = await store.finishSaving { count in
                let alert = NSAlert()
                alert.messageText = "有 \(count) 项选片标记尚未保存"
                alert.informativeText = "不保存就退出会丢失这些修改。原始媒体文件不会改变。"
                alert.addButton(withTitle: "重新保存")
                alert.addButton(withTitle: "取消退出")
                alert.addButton(withTitle: "不保存并退出").hasDestructiveAction = true
                switch alert.runModal() {
                case .alertFirstButtonReturn: return .retry
                case .alertThirdButtonReturn: return .discard
                default: return .cancel
                }
            }
            sender.reply(toApplicationShouldTerminate: mayQuit)
        }
        return .terminateLater
    }
}

private struct ViewerWindow: View {
    @State private var browser: BrowserModel

    init(folders: FolderCatalog, history: MovieHistory) {
        _browser = State(initialValue: BrowserModel(folders: folders, history: history))
    }

    var body: some View {
        ContentView(browser: browser)
            .onAppear { browser.restoreFolders() }
            .onOpenURL { browser.openExternal($0) }
    }
}

private struct BrowserKey: FocusedValueKey {
    typealias Value = BrowserModel
}

extension FocusedValues {
    var browser: BrowserModel? {
        get { self[BrowserKey.self] }
        set { self[BrowserKey.self] = newValue }
    }
}
