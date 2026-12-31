import CryptoKit
import Foundation

// 用随应用分发的公钥独立复核发布文件，验证机器无需访问签名钥匙串。
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("更新包校验失败 · \(message)\n".utf8))
    exit(1)
}

func verify(directory: URL, version: String, publicKey: String, name: String) throws {
    guard let rawKey = Data(base64Encoded: publicKey) else { fail("公钥格式错误") }
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
    let feed = try Data(contentsOf: directory.appending(path: "appcast.xml"))
    // Sparkle 2 的 XML 签名覆盖末尾签名注释之前的原始字节，不能重新序列化。
    let marker = Data("<!-- sparkle-signatures:\n".utf8)
    guard let range = feed.range(of: marker, options: .backwards) else { fail("缺少清单签名") }
    let body = feed.prefix(upTo: range.lowerBound)
    let trailer = String(decoding: feed[range.upperBound...], as: UTF8.self).split(separator: "\n")
    guard trailer.count == 3, trailer[0].hasPrefix("edSignature: "), trailer[1] == "length: \(body.count)",
        trailer[2] == "-->",
        let signature = Data(base64Encoded: String(trailer[0].dropFirst("edSignature: ".count))),
        key.isValidSignature(signature, for: body)
    else { fail("清单签名无效") }

    let document = try XMLDocument(data: body, options: [.nodeLoadExternalEntitiesNever])
    guard let channel = document.rootElement()?.elements(forName: "channel").first,
        channel.elements(forName: "sparkle:bundleIdentifier").compactMap(\.stringValue) == ["com.cacr.frameisle"],
        channel.elements(forName: "item").count == 1, let item = channel.elements(forName: "item").first,
        item.elements(forName: "sparkle:version").first?.stringValue == version,
        item.elements(forName: "sparkle:shortVersionString").first?.stringValue == version,
        item.elements(forName: "sparkle:minimumSystemVersion").first?.stringValue != nil,
        item.elements(forName: "enclosure").count == 1, let asset = item.elements(forName: "enclosure").first
    else { fail("应用标识、版本、系统要求或附件不符") }

    // 只读取构建脚本指定的文件，清单中的 URL 不参与本地路径拼接。
    guard name.hasSuffix(".dmg"), !name.contains("/") else { fail("安装包名称无效") }
    let base = "https://github.com/cacr92/CaCrFrameIsle/releases/download/v\(version)"
    guard asset.attribute(forName: "url")?.stringValue == "\(base)/\(name)" else { fail("下载地址不符") }
    let dmg = try Data(contentsOf: directory.appending(path: name), options: .mappedIfSafe)
    guard asset.attribute(forName: "length")?.stringValue == String(dmg.count),
        let encoded = asset.attribute(forName: "sparkle:edSignature")?.stringValue,
        let signature = Data(base64Encoded: encoded), key.isValidSignature(signature, for: dmg)
    else { fail("磁盘映像大小或签名无效") }
}

let arguments = CommandLine.arguments
guard arguments.count == 5 else { fail("需要目录、版本号、公钥和安装包名称") }
do {
    try verify(
        directory: URL(fileURLWithPath: arguments[1]), version: arguments[2], publicKey: arguments[3],
        name: arguments[4])
    print("已验证 GitHub 更新清单、版本和磁盘映像签名 · \(arguments[2])")
} catch {
    fail(error.localizedDescription)
}
