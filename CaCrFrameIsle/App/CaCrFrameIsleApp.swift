import AppKit
import SwiftUI

#if !FRAMEISLE_TEST_HOST
    @main
#endif
struct CaCrFrameIsleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var folders = FolderCatalog(defaults: .standard)
    @FocusedValue(\.browser) private var browser
    private let updates = SoftwareUpdates()

    var body: some Scene {
        WindowGroup("CaCrFrameIsle") {
            ViewerWindow(folders: folders)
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
            SidebarCommands()
            CommandGroup(after: .sidebar) {
                Button(browser?.immersive == true ? "退出无边框查看" : "无边框查看") {
                    browser?.immersive.toggle()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(browser?.selected == nil && browser?.immersive != true)
                Divider()
                Button("上一个") { browser?.move(by: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .disabled(browser?.canMove(by: -1) != true)
                Button("下一个") { browser?.move(by: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .disabled(browser?.canMove(by: 1) != true)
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
}

private struct ViewerWindow: View {
    @State private var browser: BrowserModel

    init(folders: FolderCatalog) {
        _browser = State(initialValue: BrowserModel(folders: folders))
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
