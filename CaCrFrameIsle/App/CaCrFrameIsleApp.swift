import AppKit
import SwiftUI

@main
struct CaCrFrameIsleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @FocusedValue(\.browser) private var browser

    var body: some Scene {
        WindowGroup("CaCrFrameIsle") {
            ViewerWindow()
        }
        .defaultSize(width: 1060, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button("打开文件…") { browser?.choose(.files) }
                    .keyboardShortcut("o")
                    .disabled(browser == nil)
                Button("打开文件夹…") { browser?.choose(.folder) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(browser == nil)
            }
            SidebarCommands()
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
    @State private var browser = BrowserModel()

    var body: some View {
        ContentView(browser: browser)
            .onOpenURL { browser.open([$0]) }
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
