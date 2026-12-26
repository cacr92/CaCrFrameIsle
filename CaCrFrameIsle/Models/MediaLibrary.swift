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
    let name: String

    init(url: URL, kind: MediaKind, folderAccess: MediaFile?) {
        self.url = url
        self.kind = kind
        self.folderAccess = folderAccess
        name = url.lastPathComponent
    }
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
        var items: [MediaItem] = []
        if directory {
            try enumerate(first.url) { url in
                if let item = inspect(url, folder: first) { items.append(item) }
            }
            try sort(&items)
        } else {
            var seen = Set<URL>()
            for url in urls {
                try Task.checkCancellation()
                if seen.insert(url).inserted, let item = inspect(url, folder: nil) { items.append(item) }
            }
        }
        try Task.checkCancellation()
        return Self(items: items, folder: directory ? first.url : nil)
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey]

    private static func inspect(_ url: URL, folder: MediaFile?) -> MediaItem? {
        let access = folder ?? MediaFile(url)
        let values = try? withExtendedLifetime(access) { try url.resourceValues(forKeys: keys) }
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
            let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension),
            let kind = MediaKind(type)
        else { return nil }
        return MediaItem(url: url, kind: kind, folderAccess: folder)
    }

    static func enumerate(_ folder: URL, visit: (URL) -> Void) throws {
        try Task.checkCancellation()
        var failure: Error?
        guard
            let iterator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
                errorHandler: { _, error in
                    failure = error
                    return false
                })
        else { throw CocoaError(.fileReadUnknown) }
        while true {
            try Task.checkCancellation()
            guard let url = iterator.nextObject() as? URL else { break }
            autoreleasepool { visit(url) }
        }
        if let failure { throw failure }
    }

    static func sort(_ items: inout [MediaItem], check: () throws -> Void = Task.checkCancellation) throws {
        try check()
        try items.sort { left, right in
            try check()
            let order = left.name.localizedStandardCompare(right.name)
            if order == .orderedSame { return left.url.absoluteString < right.url.absoluteString }
            return order == .orderedAscending
        }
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
