import Foundation
import UniformTypeIdentifiers

enum MediaKind: String, CaseIterable, Sendable {
    case photo = "图片"
    case movie = "视频"

    init?(_ type: UTType) {
        if type.conforms(to: .image) {
            self = .photo
        } else if type.conforms(to: .movie) {
            self = .movie
        } else {
            return nil
        }
    }
}

struct MediaItem: Identifiable, Sendable {
    let url: URL
    let kind: MediaKind
    // A folder grant must outlive scanning, including thumbnail requests still in flight.
    let folderAccess: MediaFile?

    var id: URL { url }
    var name: String { url.lastPathComponent }
}

struct MediaLibrary: Sendable, Identifiable {
    let id = UUID()
    let items: [MediaItem]
    let folder: URL?

    static func read(_ urls: [URL]) async throws -> Self {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let first = MediaFile(urls[0])
        let directory =
            urls.count == 1 && (try? first.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey]
        let candidates =
            directory
            ? try FileManager.default.contentsOfDirectory(
                at: first.url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            ) : urls
        var items: [MediaItem] = []
        var seen = Set<URL>()
        for url in candidates {
            try Task.checkCancellation()
            guard seen.insert(url).inserted else { continue }
            // Release individual Powerbox grants after inspecting their type. Reopen on demand.
            let access = directory ? first : MediaFile(url)
            let values = try? withExtendedLifetime(access) { try url.resourceValues(forKeys: keys) }
            guard values?.isRegularFile == true, values?.isSymbolicLink != true,
                let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension),
                let kind = MediaKind(type)
            else { continue }
            items.append(MediaItem(url: url, kind: kind, folderAccess: directory ? first : nil))
        }
        if directory {
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return Self(items: items, folder: directory ? first.url : nil)
    }
}

/// A window owns its own selection. Filtering retains the selected URL when possible.
@MainActor @Observable
final class BrowserModel {
    private(set) var library: MediaLibrary?
    private(set) var visible: [MediaItem] = []
    private(set) var index: Int?
    private struct Filter: Equatable {
        var query = ""
        var kind: MediaKind?
    }

    private var filter = Filter() {
        didSet {
            if filter != oldValue { refilter() }
        }
    }

    var query: String {
        get { filter.query }
        set { filter.query = newValue }
    }

    var kind: MediaKind? {
        get { filter.kind }
        set { filter.kind = newValue }
    }

    func clearFilters() {
        filter = Filter()
    }

    var showInfo = false
    var openError: String?
    var isLoading = false
    var picker: Picker = .files
    var isPicking = false
    var request: OpenRequest?

    enum Picker {
        case files, folder
    }

    struct OpenRequest: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    var selected: MediaItem? {
        guard let index, visible.indices.contains(index) else { return nil }
        return visible[index]
    }

    func choose(_ picker: Picker) {
        self.picker = picker
        isPicking = true
    }

    func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        request = OpenRequest(urls: urls)
    }

    func load(_ pending: OpenRequest) async {
        guard request?.id == pending.id else { return }
        defer {
            if request?.id == pending.id {
                isLoading = false
                request = nil
            }
        }
        guard !Task.isCancelled else { return }
        isLoading = true
        do {
            let result = try await MediaLibrary.read(pending.urls)
            guard request?.id == pending.id, !Task.isCancelled else { return }
            guard !result.items.isEmpty else {
                openError = result.folder == nil ? "请选择可读取的图片或视频。" : "这个文件夹的当前层级没有可浏览的图片或视频。"
                return
            }
            library = nil
            clearFilters()
            library = result
            visible = result.items
            index = 0
            openError = nil
        } catch {
            if !Task.isCancelled && request?.id == pending.id { openError = error.localizedDescription }
        }
    }

    func select(_ url: URL?) {
        if let url, let match = visible.firstIndex(where: { $0.id == url }) { index = match }
    }

    func canMove(by offset: Int) -> Bool {
        guard let index else { return false }
        return visible.indices.contains(index + offset)
    }

    func move(by offset: Int) {
        if canMove(by: offset) { index = index.map { $0 + offset } }
    }

    private func refilter() {
        let previous = selected?.id
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visible =
            library?.items.filter {
                (kind == nil || kind == $0.kind) && (term.isEmpty || $0.name.localizedStandardContains(term))
            } ?? []
        index = visible.firstIndex { $0.id == previous } ?? visible.indices.first
    }
}
