// swift-tools-version: 5.9
import CryptoKit
import Foundation
import PackageDescription

// 与 Sparkle 官方 SwiftPM 包使用同一份二进制和校验值。共享测试机从输入快照离线解析。
let url =
    "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip"
let checksum = "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
let archive = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Sparkle.zip")
let target: Target
if FileManager.default.fileExists(atPath: archive.path) {
    let data = try Data(contentsOf: archive, options: .mappedIfSafe)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard digest == checksum else { fatalError("Sparkle.zip 与锁定的校验值不符") }
    target = .binaryTarget(name: "Sparkle", path: "Sparkle.zip")
} else {
    target = .binaryTarget(name: "Sparkle", url: url, checksum: checksum)
}

let package = Package(
    name: "Sparkle",
    platforms: [.macOS(.v12)],
    products: [.library(name: "Sparkle", targets: ["Sparkle"])],
    targets: [target])
