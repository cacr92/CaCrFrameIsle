import AppKit
import Combine
import Foundation
import Sparkle

typealias UpdateRestartPrompt = @MainActor (_ version: String) -> Bool

/// 自动下载完成并准备好安装后，由应用决定立即重启还是等到正常退出时安装。
@MainActor
final class UpdateInstallationDelegate: NSObject, SPUUpdaterDelegate {
    private let restartPrompt: UpdateRestartPrompt

    init(restartPrompt: @escaping UpdateRestartPrompt) {
        self.restartPrompt = restartPrompt
        super.init()
    }

    @discardableResult
    func handleDownloadedUpdate(
        version: String, installImmediately: () -> Void
    ) -> Bool {
        guard restartPrompt(version) else { return false }
        installImmediately()
        return true
    }

    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping @Sendable () -> Void
    ) -> Bool {
        // 返回 true 仅在立即重启时由应用接管；选择“稍后”返回 false，让 Sparkle
        // 结束本次更新周期并继续后续检查，安装器仍在正常退出时完成安装。
        handleDownloadedUpdate(version: item.displayVersionString) {
            immediateInstallHandler()
        }
    }
}

/// 每个进程只启动一个更新器。检查周期和偏好由 Sparkle 保存，所有窗口共享同一份状态。
@MainActor
final class SoftwareUpdates: ObservableObject {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"

    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticDownloads = false
    @Published private(set) var lastCheck: Date?
    private(set) var startError: String?
    private let updater: SPUUpdater
    private let installationHandler: UpdateInstallationDelegate

    convenience init(host: Bundle = .main) {
        self.init(host: host, restartPrompt: { version in Self.presentRestartPrompt(for: version) })
    }

    init(host: Bundle, restartPrompt: @escaping UpdateRestartPrompt) {
        installationHandler = UpdateInstallationDelegate(restartPrompt: restartPrompt)
        let driver = SPUStandardUserDriver(hostBundle: host, delegate: nil)
        updater = SPUUpdater(
            hostBundle: host, applicationBundle: host, userDriver: driver, delegate: installationHandler)
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automaticDownloads)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)

        #if DEBUG
            // TEST_HOST 也会初始化 App。测试不能联网、恢复待安装任务或弹出更新窗口。
            let environment = ProcessInfo.processInfo.environment
            if environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil {
                return
            }
        #endif
        do {
            try updater.start()
        } catch {
            startError = "无法启动更新检查。请从 GitHub 下载最新版本。"
        }
    }

    func check() {
        guard updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }

    func setAutomaticChecks(_ enabled: Bool) {
        updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticDownloads(_ enabled: Bool) {
        guard updater.automaticallyChecksForUpdates && updater.allowsAutomaticUpdates else { return }
        updater.automaticallyDownloadsUpdates = enabled
    }

    private static func presentRestartPrompt(for version: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "更新已下载"
        alert.informativeText =
            "CaCrFrameIsle \(version) 已准备好安装。是否立即重新启动？选择“稍后”后可以继续使用当前版本，更新将在下次退出应用时自动安装。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "立即重新启动")
        alert.addButton(withTitle: "稍后")
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        NSApplication.shared.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
