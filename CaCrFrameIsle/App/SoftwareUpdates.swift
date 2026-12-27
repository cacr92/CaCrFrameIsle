import Combine
import Foundation
import Sparkle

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

    init(host: Bundle = .main) {
        let driver = SPUStandardUserDriver(hostBundle: host, delegate: nil)
        updater = SPUUpdater(hostBundle: host, applicationBundle: host, userDriver: driver, delegate: nil)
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
}
