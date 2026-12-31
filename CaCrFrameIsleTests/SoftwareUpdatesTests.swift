import Foundation
import Sparkle
import Testing

@testable import CaCrFrameIsle

@MainActor
struct SoftwareUpdatesTests {
    @Test func signedGitHubFeedAndSandboxServices() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["CFBundleVersion"] as? String == SoftwareUpdates.version)
        #expect(
            info["SUFeedURL"] as? String
                == "https://github.com/cacr92/CaCrFrameIsle/releases/latest/download/appcast.xml")
        let key = try #require(info["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: key)?.count == 32)
        for name in [
            "SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction",
            "SUEnableInstallerLauncherService", "SUEnableDownloaderService", "SUEnableAutomaticChecks",
        ] {
            #expect(info[name] as? Bool == true)
        }
        #expect(info["SUSignedFeedFailureExpirationInterval"] as? Int == 0)
        #expect(info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false)
        #expect(info["SUScheduledCheckInterval"] as? Int == 86400)
        #expect(info["SUAutomaticallyUpdate"] as? Bool == true)
        let framework = Bundle(for: SPUUpdater.self)
        for name in ["Downloader", "Installer"] {
            let service = framework.bundleURL.appending(path: "XPCServices/\(name).xpc")
            #expect(Bundle(url: service)?.executableURL != nil)
        }
    }

    @Test func comparesNumericVersionsIncludingPatchReleases() {
        let comparison = SUStandardVersionComparator.default
        #expect(comparison.compareVersion("0.0.9", toVersion: "0.0.10") == .orderedAscending)
        #expect(comparison.compareVersion("1.10.1", toVersion: "1.9.9") == .orderedDescending)
        #expect(comparison.compareVersion("1.2.3", toVersion: "1.2.3") == .orderedSame)
    }

    @Test func sparkleAcceptsConfigurationWithoutSchedulingDownloads() async throws {
        try await withTestBundle(automaticChecks: false) { bundle in
            let driver = SPUStandardUserDriver(hostBundle: bundle, delegate: nil)
            let updater = SPUUpdater(
                hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: nil)
            // 让 Sparkle 自己验证公钥、XPC 服务和清单配置。禁止调度任何网络请求。
            try #require(!updater.automaticallyChecksForUpdates)
            try updater.start()
            await Task.yield()
            #expect(updater.canCheckForUpdates && updater.lastUpdateCheckDate == nil)
            #expect(updater.updateCheckInterval == 86400)
            #expect(
                updater.feedURL?.absoluteString
                    == "https://github.com/cacr92/CaCrFrameIsle/releases/latest/download/appcast.xml")
        }
    }

    @Test func preferencesStayInSyncWithoutStartingAnUpdate() async throws {
        try await withTestBundle(automaticChecks: true) { bundle in
            let updates = SoftwareUpdates(host: bundle)
            let settings = UpdateSettings(updates: updates)
            try #require(!updates.canCheck && updates.startError == nil)
            #expect(settings.checks.wrappedValue && settings.downloads.wrappedValue)
            settings.downloads.wrappedValue = false
            #expect(!updates.automaticDownloads)
            settings.checks.wrappedValue = false
            #expect(!settings.checks.wrappedValue && !settings.downloads.wrappedValue)
            settings.downloads.wrappedValue = true
            updates.check()
            #expect(!updates.canCheck && updates.lastCheck == nil)
            settings.checks.wrappedValue = true
            #expect(updates.automaticChecks && !updates.automaticDownloads)
            settings.downloads.wrappedValue = true
            #expect(updates.automaticDownloads)
            let restored = SoftwareUpdates(host: bundle)
            #expect(restored.automaticChecks && restored.automaticDownloads)
        }
    }

    @Test func downloadedUpdateHonorsRestartChoice() {
        var prompted: [String] = []
        let later = UpdateInstallationDelegate { version in
            prompted.append(version)
            return false
        }
        var installedImmediately = false
        #expect(
            !later.handleDownloadedUpdate(version: "0.0.4") {
                installedImmediately = true
            })
        #expect(prompted == ["0.0.4"] && !installedImmediately)
        #expect(
            later.responds(
                to: NSSelectorFromString("updater:willInstallUpdateOnQuit:immediateInstallationBlock:")))

        let immediate = UpdateInstallationDelegate { _ in true }
        #expect(
            immediate.handleDownloadedUpdate(version: "0.0.4") {
                installedImmediately = true
            })
        #expect(installedImmediately)
    }
}

@MainActor
func withTestBundle(
    automaticChecks: Bool, test: @MainActor (Bundle) async throws -> Void
) async throws {
    // 让 Sparkle 使用一次性包标识，避免在测试宿主的偏好域写入任何选项。
    let identifier = "com.cacr.frameisle.tests.\(UUID())"
    let root = FileManager.default.temporaryDirectory.appending(path: "\(identifier).app")
    let contents = root.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    defer {
        UserDefaults.standard.removePersistentDomain(forName: identifier)
        try? FileManager.default.removeItem(at: root)
    }
    var info = try #require(Bundle.main.infoDictionary)
    info["CFBundleIdentifier"] = identifier
    info["SUEnableAutomaticChecks"] = automaticChecks
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: contents.appending(path: "Info.plist"))
    let bundle = try #require(Bundle(url: root))
    try await test(bundle)
}
