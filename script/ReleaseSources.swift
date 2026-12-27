import CryptoKit
import Darwin
import Foundation
import SwiftParser
import SwiftSyntax

// 只用相对路径和源码信息，确保不同工作树、CI 和本机生成相同的名字。
func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

func writeIfChanged(_ data: Data, to url: URL) throws {
    if (try? Data(contentsOf: url)) != data {
        try data.write(to: url, options: .atomic)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func transform(_ source: String, path: String, filename: String) -> (String, Int) {
    let tree = Parser.parse(source: source)
    guard !tree.hasError, tree.description.utf8.elementsEqual(source.utf8) else {
        fail("无法无损解析 \(path)")
    }

    // 只改类型声明，在原作用域保留编译期别名。由 Swift 自己解析跨文件引用、
    // 嵌套类型和框架同名符号（例如 BrowserModel.Picker 和 SwiftUI.Picker）。
    var bytes = Array(source.utf8)
    var count = 0
    for token in tree.tokens(viewMode: .sourceAccurate).reversed() {
        guard let node = token.parent,
            let declaration = node.asProtocol(DeclGroupSyntax.self),
            let named = node.asProtocol(NamedDeclSyntax.self), named.name == token,
            let generic = node.asProtocol(WithGenericParametersSyntax.self),
            generic.genericParameterClause == nil
        else { continue }
        let modifiers = declaration.modifiers.map { $0.name.text }
        guard !modifiers.contains(where: { ["public", "open", "package"].contains($0) }),
            declaration.attributes.allSatisfy({ attribute in
                guard let name = attribute.as(AttributeSyntax.self)?.attributeName.trimmedDescription else {
                    return false
                }
                return ["MainActor", "Observable"].contains(name)
            })
        else { continue }

        let access = modifiers.first { ["private", "fileprivate"].contains($0) }.map { $0 + " " } ?? ""
        let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = token.endPositionBeforeTrailingTrivia.utf8Offset
        let alias = "T" + digest("\(path):\(start):\(token.text)").prefix(16)
        let binding = "\(access)typealias \(token.text) = \(alias); "
        bytes.replaceSubrange(start..<end, with: alias.utf8)
        bytes.insert(contentsOf: binding.utf8, at: node.positionAfterSkippingLeadingTrivia.utf8Offset)
        count += 1
    }
    let result = "#sourceLocation(file: \"\(filename)\", line: 1)\n" + String(decoding: bytes, as: UTF8.self)
    guard !Parser.parse(source: result).hasError else { fail("混淆后的 Swift 语法无效 · \(path)") }
    return (result, count)
}

func prepare(source: URL, derived: URL) throws {
    let output = derived.appendingPathComponent("ReleaseSources")
    let manager = FileManager.default
    // Foundation 的 resolvingSymlinksInPath 会把 /private/tmp 缩写回 /tmp。
    guard let resolved = realpath(source.path, nil) else { fail("无法解析应用源码目录") }
    defer { free(resolved) }
    let root = URL(fileURLWithPath: String(cString: resolved))
    guard
        let files = manager.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles],
            errorHandler: { url, error in
                fail("读取 \(url.lastPathComponent) 失败 · \(error)")
            })
    else { fail("找不到应用源码目录") }

    var entries = [[String: String]]()
    var hashes = [String]()
    var total = 0
    for case let url as URL in files where url.pathExtension == "swift" {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            fail("无效的 Swift 文件 · \(url.lastPathComponent)")
        }
        guard url.path.hasPrefix(root.path + "/") else { fail("源码路径超出应用目录") }
        let path = String(url.path.dropFirst(root.path.count + 1))
        let filename = "S\(digest(path).prefix(16)).swift"
        let target = output.appendingPathComponent(filename)
        let original = try String(contentsOf: url, encoding: .utf8)
        let (result, count) = transform(original, path: path, filename: filename)
        try writeIfChanged(Data(result.utf8), to: target)
        hashes.append(digest(result))
        total += count
        // 目录枚举会解析符号链接，Swift 驱动可能仍使用 Xcode 传入的路径（如 /tmp）。
        for name in Set([url.path, source.appendingPathComponent(path).path]) {
            entries.append(["type": "file", "name": name, "external-contents": target.path])
        }
    }
    guard total > 0 else { fail("没有生成 Release 混淆类型") }
    entries.sort { $0["name", default: ""] < $1["name", default: ""] }
    let data = try JSONSerialization.data(withJSONObject: ["version": 0, "roots": entries], options: .sortedKeys)
    try writeIfChanged(data, to: output.appendingPathComponent("overlay.json"))

    // 把副本的实际内容纳入 Xcode 的 Swift 编译依赖。仅工具发生变化时也不能复用旧目标文件。
    let inputs = """
        // \(digest(hashes.sorted().joined()))
        #if DEBUG
        #error("Release 不能启用 DEBUG")
        #endif
        """
    try writeIfChanged(Data(inputs.utf8), to: derived.appendingPathComponent("ReleaseInputs.swift"))
    print("Release 已生成 \(hashes.count) 份源码副本，混淆 \(total) 个内部类型")
}

guard CommandLine.arguments.count == 3 else { fail("请指定源码目录和输出目录") }
do {
    try prepare(
        source: URL(fileURLWithPath: CommandLine.arguments[1]),
        derived: URL(fileURLWithPath: CommandLine.arguments[2]))
} catch {
    fail("生成 Release 源码失败 · \(error)")
}
