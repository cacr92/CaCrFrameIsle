import CryptoKit
import Foundation
import Observation

enum ReviewLabel: String, CaseIterable, Codable, Sendable {
    case none
    case red
    case yellow
    case green
    case blue
    case purple

    var title: String {
        switch self {
        case .none: "无色标"
        case .red: "红色"
        case .yellow: "黄色"
        case .green: "绿色"
        case .blue: "蓝色"
        case .purple: "紫色"
        }
    }
}

enum ReviewPick: Int, CaseIterable, Codable, Sendable {
    case reject = -1
    case none = 0
    case keep = 1

    var title: String {
        switch self {
        case .reject: "已淘汰"
        case .none: "未标记"
        case .keep: "已保留"
        }
    }
}

struct ReviewMark: Codable, Equatable, Sendable {
    var rating: Int
    var label: ReviewLabel
    var pick: ReviewPick

    init(rating: Int = 0, label: ReviewLabel = .none, pick: ReviewPick = .none) {
        self.rating = min(5, max(0, rating))
        self.label = label
        self.pick = pick
    }

    var isEmpty: Bool { rating == 0 && label == .none && pick == .none }
}

enum ReviewXMP {
    static func string(for mark: ReviewMark, url: URL) -> String {
        var attributes = ["xmp:Rating=\"\(mark.rating)\"", "xmp:PickStatus=\"\(mark.pick.rawValue)\""]
        if mark.label != .none { attributes.append("xmp:Label=\"\(mark.label.rawValue.capitalized)\"") }
        attributes.append("fi:URL=\"\(escape(url.absoluteString))\"")
        return """
            <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about=""
                xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:fi="https://cacr.local/frameisle/"
                \(attributes.joined(separator: " "))/>
             </rdf:RDF>
            </x:xmpmeta>
            <?xpacket end="w"?>
            """
    }

    static func parse(_ text: String) -> (url: URL, mark: ReviewMark)? {
        guard let data = text.data(using: .utf8) else { return nil }
        let parser = XMLParser(data: data)
        let delegate = Delegate()
        parser.delegate = delegate
        guard parser.parse(), let url = delegate.url else { return nil }
        let mark = ReviewMark(
            rating: delegate.rating ?? 0, label: delegate.label ?? .none, pick: delegate.pick ?? .none)
        return (url, mark)
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var url: URL?
        var rating: Int?
        var label: ReviewLabel?
        var pick: ReviewPick?

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName qName: String?, attributes: [String: String] = [:]
        ) {
            func value(_ suffix: String) -> String? {
                attributes.first { $0.key == suffix || $0.key.hasSuffix(":\(suffix)") }?.value
            }
            if let parsed = value("URL").flatMap(URL.init(string:)) { url = parsed }
            if let number = value("Rating").flatMap(Int.init) { rating = number }
            if let name = value("Label") {
                label = ReviewLabel(rawValue: name.lowercased()) ?? label
            }
            if let number = value("PickStatus").flatMap(Int.init) {
                pick = ReviewPick(rawValue: number) ?? pick
            }
        }
    }
}

/// 只把评分与标记写入应用容器中的 XMP 边车文件，不修改原图或用户目录。
@MainActor @Observable
final class ReviewMarksStore {
    static let shared = ReviewMarksStore()

    private(set) var marks: [URL: ReviewMark] = [:]
    private(set) var failures: [URL: String] = [:]
    private(set) var isLoading = true
    private var undoStack: [(url: URL, previous: ReviewMark)] = []
    private let archive: ReviewArchive
    private let viewers = NSHashTable<BrowserModel>.weakObjects()
    private var pending: [URL: UUID] = [:]
    @ObservationIgnored private var worker: Task<Void, Never>?

    var canUndo: Bool { !undoStack.isEmpty }
    var isSaving: Bool { !pending.isEmpty }
    var hasUnsavedChanges: Bool { isSaving || !failures.isEmpty }

    init(directory: URL? = nil) {
        archive = ReviewArchive(directory: directory ?? Self.defaultDirectory())
        worker = Task {
            var snapshot = await archive.load()
            // 加载期间已编辑的条目（包括清空）优先于磁盘快照。
            for url in pending.keys {
                if let previous = snapshot[url], let index = undoStack.firstIndex(where: { $0.url == url }) {
                    undoStack[index].previous = previous
                }
                snapshot[url] = marks[url]
            }
            marks = snapshot
            isLoading = false
            refreshFilters()
            await drain()
        }
    }

    func observe(_ browser: BrowserModel) {
        viewers.add(browser)
    }

    private func refreshFilters() {
        for browser in viewers.allObjects where browser.hasMarkFilter { browser.refilter() }
    }

    func mark(for url: URL) -> ReviewMark {
        marks[url] ?? ReviewMark()
    }

    func set(_ mark: ReviewMark, for url: URL) {
        let previous = self.mark(for: url)
        guard previous != mark else {
            if failures[url] != nil { enqueue(url) }
            return
        }
        undoStack.append((url, previous))
        if undoStack.count > 100 { undoStack.removeFirst() }
        apply(mark, to: url)
    }

    @discardableResult
    func undo() -> Bool {
        guard let entry = undoStack.popLast() else { return false }
        apply(entry.previous, to: entry.url)
        return true
    }

    func clearUndo() {
        undoStack.removeAll()
    }

    private func apply(_ mark: ReviewMark, to url: URL) {
        marks[url] = mark.isEmpty ? nil : mark
        enqueue(url)
        refreshFilters()
    }

    func retry() {
        for url in Array(failures.keys) { enqueue(url) }
    }

    enum QuitChoice {
        case retry, cancel, discard
    }

    func finishSaving(decide: (Int) -> QuitChoice) async -> Bool {
        while true {
            await flush()
            guard !failures.isEmpty else { return true }
            switch decide(failures.count) {
            case .retry: retry()
            case .cancel: return false
            case .discard: return true
            }
        }
    }

    func flush() async {
        while let worker { await worker.value }
    }

    private func enqueue(_ url: URL) {
        failures[url] = nil
        pending[url] = UUID()
        if worker == nil { worker = Task { await drain() } }
    }

    private func drain() async {
        // 同一文件只排队一次。等待磁盘期间若发生修改或撤销，旧结果不能清除新请求。
        while let (url, revision) = pending.first {
            let failure = await archive.save(mark(for: url), for: url)
            guard pending[url] == revision else { continue }
            failures[url] = failure
            pending[url] = nil
        }
        worker = nil
    }

    private static func defaultDirectory() -> URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "CaCrFrameIsle/ReviewMarks", directoryHint: .isDirectory)
    }
}

private actor ReviewArchive {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func load() -> [URL: ReviewMark] {
        var result: [URL: ReviewMark] = [:]
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)
        else { return result }
        for file in files where file.pathExtension == "xmp" {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                let parsed = ReviewXMP.parse(text)
            else { continue }
            if !parsed.mark.isEmpty { result[parsed.url] = parsed.mark }
        }
        return result
    }

    func save(_ mark: ReviewMark, for url: URL) -> String? {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let file = directory.appending(path: digest + ".xmp")
        do {
            if mark.isEmpty {
                // 避免 removeItem 递归删除误占边车路径的目录。
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    return "标记路径不是普通文件。"
                }
                try FileManager.default.removeItem(at: file)
            } else {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try ReviewXMP.string(for: mark, url: url).write(to: file, atomically: true, encoding: .utf8)
            }
            return nil
        } catch {
            if let code = (error as? CocoaError)?.code {
                if mark.isEmpty && (code == .fileNoSuchFile || code == .fileReadNoSuchFile) { return nil }
                if code == .fileWriteFileExists { return "保存位置已被占用，请恢复标记目录后重试。" }
            }
            return (error as NSError).localizedFailureReason ?? error.localizedDescription
        }
    }
}
